module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);

    // ---------------- register state ----------------
    logic [1:0]  spr_q, espr_q, icnt_q;
    logic        cpha_q, cpol_q, res5_q, spe_q, spie_q;
    logic [3:0]  res4_q;
    logic        spif_q, wcol_q;
    logic [1:0]  bcnt_q;

    // ---------------- engine state ----------------
    logic        busy_q;
    logic [11:0] cnt_q;
    logic [4:0]  ecnt_q;
    logic [7:0]  shreg_q, rx_q;
    logic        sck_q, mosi_q;

    // ---------------- combinational helpers ----------------
    logic        acc, wr_spdr, wr_spsr, rd_spdr, start, tick, done;
    logic        leading, sample_e, shift_e, block_end;
    logic [3:0]  rate;
    logic [11:0] half;
    logic        wempty, wfull, rempty, rfull;
    logic [7:0]  wdout, rdout, rx_next, rx_final, rd_mux;

    assign rate      = {espr_q, spr_q};
    assign acc       = cyc_i & stb_i & ~ack_o;
    assign wr_spdr   = acc & we_i  & (adr_i == 2'd2) & spe_q;
    assign wr_spsr   = acc & we_i  & (adr_i == 2'd1);
    assign rd_spdr   = acc & ~we_i & (adr_i == 2'd2);
    assign tick      = busy_q & (cnt_q == 12'd0);
    assign done      = tick & (ecnt_q == 5'd15);
    assign leading   = (sck_q == cpol_q);
    assign sample_e  = cpha_q ? ~leading : leading;
    assign shift_e   = cpha_q ? leading : ~leading;
    assign start     = ~busy_q & spe_q & ~wempty;
    assign rx_next   = {rx_q[6:0], miso_i};
    assign rx_final  = sample_e ? rx_next : rx_q;
    assign block_end = done & (bcnt_q == icnt_q);

    always_comb begin
        case (rate)
            4'd0:    half = 12'd1;
            4'd1:    half = 12'd2;
            4'd2:    half = 12'd4;
            4'd3:    half = 12'd16;
            4'd4:    half = 12'd32;
            4'd5:    half = 12'd8;
            4'd6:    half = 12'd64;
            4'd7:    half = 12'd128;
            4'd8:    half = 12'd256;
            4'd9:    half = 12'd512;
            4'd10:   half = 12'd1024;
            4'd11:   half = 12'd2048;
            default: half = 12'd1;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = {spie_q, spe_q, res5_q, 1'b1, cpol_q, cpha_q, spr_q};
            2'd1:    rd_mux = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rd_mux = rdout;
            default: rd_mux = {icnt_q, res4_q, espr_q};
        endcase
    end

    // ---------------- bus interface ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            spr_q   <= 2'd0;
            cpha_q  <= 1'b0;
            cpol_q  <= 1'b0;
            res5_q  <= 1'b0;
            spe_q   <= 1'b0;
            spie_q  <= 1'b0;
            espr_q  <= 2'd0;
            res4_q  <= 4'd0;
            icnt_q  <= 2'd0;
        end else begin
            ack_o <= acc;
            if (acc) dat_o <= rd_mux;
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: begin
                        spr_q  <= dat_i[1:0];
                        cpha_q <= dat_i[2];
                        cpol_q <= dat_i[3];
                        res5_q <= dat_i[5];
                        spe_q  <= dat_i[6];
                        spie_q <= dat_i[7];
                    end
                    2'd3: begin
                        espr_q <= dat_i[1:0];
                        res4_q <= dat_i[5:2];
                        icnt_q <= dat_i[7:6];
                    end
                    default: ;
                endcase
            end
        end
    end

    // ---------------- status, interrupt and transfer engine ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            busy_q  <= 1'b0;
            sck_q   <= 1'b0;
            mosi_q  <= 1'b0;
            cnt_q   <= 12'd0;
            ecnt_q  <= 5'd0;
            shreg_q <= 8'd0;
            rx_q    <= 8'd0;
            spif_q  <= 1'b0;
            wcol_q  <= 1'b0;
            bcnt_q  <= 2'd0;
            inta_o  <= 1'b0;
        end else begin
            inta_o <= spif_q & spie_q;

            // status flags
            if (!spe_q) begin
                spif_q <= 1'b0;
                wcol_q <= 1'b0;
                bcnt_q <= 2'd0;
            end else begin
                if (wr_spsr && dat_i[6]) wcol_q <= 1'b0;
                if (wr_spdr && wfull)    wcol_q <= 1'b1;
                if (wr_spsr && dat_i[7]) spif_q <= 1'b0;
                if (block_end) begin
                    spif_q <= 1'b1;
                    bcnt_q <= 2'd0;
                end else if (done) begin
                    bcnt_q <= bcnt_q + 2'd1;
                end
            end

            // transfer engine
            if (!spe_q) begin
                busy_q <= 1'b0;
                sck_q  <= 1'b0;
                cnt_q  <= 12'd0;
                ecnt_q <= 5'd0;
            end else if (!busy_q) begin
                sck_q <= cpol_q;
                if (start) begin
                    busy_q  <= 1'b1;
                    ecnt_q  <= 5'd0;
                    cnt_q   <= half;
                    mosi_q  <= wdout[7];
                    shreg_q <= cpha_q ? wdout : {wdout[6:0], 1'b0};
                end
            end else if (cnt_q == 12'd0) begin
                cnt_q  <= half - 12'd1;
                sck_q  <= ~sck_q;
                ecnt_q <= ecnt_q + 5'd1;
                if (sample_e) rx_q <= rx_next;
                if (shift_e) begin
                    mosi_q  <= shreg_q[7];
                    shreg_q <= {shreg_q[6:0], 1'b0};
                end
                if (done) busy_q <= 1'b0;
            end else begin
                cnt_q <= cnt_q - 12'd1;
            end
        end
    end

    // ---------------- FIFOs ----------------
    spi_fifo u_wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe_q),
        .push  (wr_spdr),
        .pop   (start),
        .din   (dat_i),
        .dout  (wdout),
        .empty (wempty),
        .full  (wfull)
    );

    spi_fifo u_rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe_q),
        .push  (done),
        .pop   (rd_spdr),
        .din   (rx_final),
        .dout  (rdout),
        .empty (rempty),
        .full  (rfull)
    );

    assign sck_o  = sck_q;
    assign mosi_o = mosi_q;

endmodule

// 4-entry synchronous-clear FIFO
module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp_q, rp_q;
    logic [2:0] cnt_q;
    logic       do_push, do_pop;

    assign do_push = push & ~full;
    assign do_pop  = pop  & ~empty;
    assign dout    = mem[rp_q];
    assign empty   = (cnt_q == 3'd0);
    assign full    = (cnt_q == 3'd4);

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp_q] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp_q  <= 2'd0;
            rp_q  <= 2'd0;
            cnt_q <= 3'd0;
        end else if (clr) begin
            wp_q  <= 2'd0;
            rp_q  <= 2'd0;
            cnt_q <= 3'd0;
        end else begin
            if (do_push) wp_q <= wp_q + 2'd1;
            if (do_pop)  rp_q <= rp_q + 2'd1;
            if (do_push && !do_pop)      cnt_q <= cnt_q + 3'd1;
            else if (do_pop && !do_push) cnt_q <= cnt_q - 3'd1;
        end
    end
endmodule
