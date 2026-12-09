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
    logic [7:0] mem [4];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop)
                rp <= rp + 2'd1;
            if (do_push && !do_pop)
                cnt <= cnt + 3'd1;
            else if (do_pop && !do_push)
                cnt <= cnt - 3'd1;
        end
    end
endmodule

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
    // Registers
    logic [7:0]  spcr_q;
    logic [7:0]  sper_q;
    logic        spif;
    logic        wcol;
    logic [1:0]  tcnt;

    // Engine state
    logic        busy;
    logic [3:0]  ecnt;
    logic [11:0] hcnt;
    logic        sck_r;
    logic        mosi_r;
    logic [7:0]  tx;
    logic [7:0]  rx;

    // Decoded control
    logic        spe;
    logic        spie;
    logic        cpol;
    logic        cpha;
    logic [11:0] hm1;
    logic        acc;
    logic        tick;
    logic        done;

    // FIFO signals
    logic [7:0]  wf_dout;
    logic        wf_empty;
    logic        wf_full;
    logic        wf_push;
    logic        wf_pop;
    logic [7:0]  rf_dout;
    logic        rf_empty;
    logic        rf_full;
    logic        rf_push;
    logic        rf_pop;
    logic [7:0]  rf_din;

    assign spe  = spcr_q[6];
    assign spie = spcr_q[7];
    assign cpol = spcr_q[3];
    assign cpha = spcr_q[2];

    assign acc = cyc_i & stb_i & ~ack_o;

    // Half period minus one, from rate code {ESPR, SPR}
    always_comb begin
        case ({sper_q[1:0], spcr_q[1:0]})
            4'b0000: hm1 = 12'd0;     // period 2
            4'b0001: hm1 = 12'd1;     // period 4
            4'b0010: hm1 = 12'd3;     // period 8
            4'b0011: hm1 = 12'd15;    // period 32
            4'b0100: hm1 = 12'd31;    // period 64
            4'b0101: hm1 = 12'd7;     // period 16
            4'b0110: hm1 = 12'd63;    // period 128
            4'b0111: hm1 = 12'd127;   // period 256
            4'b1000: hm1 = 12'd255;   // period 512
            4'b1001: hm1 = 12'd511;   // period 1024
            4'b1010: hm1 = 12'd1023;  // period 2048
            4'b1011: hm1 = 12'd2047;  // period 4096
            default: hm1 = 12'd0;
        endcase
    end

    assign tick = busy & spe & (hcnt == hm1);
    assign done = tick & (ecnt == 4'd15);

    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe;
    assign wf_pop  = spe & ~busy & ~wf_empty;

    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2) & spe;
    assign rf_push = done;
    assign rf_din  = {rx[6:0], miso_i};

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .empty (wf_empty),
        .full  (wf_full)
    );

    spi_fifo u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rf_din),
        .dout  (rf_dout),
        .empty (rf_empty),
        .full  (rf_full)
    );

    assign sck_o  = spe & sck_r;
    assign mosi_o = mosi_r;
    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q <= 8'h10;
            sper_q <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            tcnt   <= 2'd0;
            dat_o  <= 8'h00;
            ack_o  <= 1'b0;
            busy   <= 1'b0;
            ecnt   <= 4'd0;
            hcnt   <= 12'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            tx     <= 8'h00;
            rx     <= 8'h00;
        end else begin
            ack_o <= acc;

            // Bus access handling
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (wf_full && spe) wcol <= 1'b1;
                        end
                        2'd3: sper_q <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr_q;
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper_q;
                        default: ;
                    endcase
                end
            end

            // Transfer engine
            if (!spe) begin
                busy  <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= 2'd0;
                sck_r <= cpol;
                ecnt  <= 4'd0;
                hcnt  <= 12'd0;
            end else if (!busy) begin
                if (!wf_empty) begin
                    busy   <= 1'b1;
                    ecnt   <= 4'd0;
                    hcnt   <= 12'd0;
                    mosi_r <= wf_dout[7];
                    tx     <= {wf_dout[6:0], 1'b0};
                end
            end else if (tick) begin
                hcnt  <= 12'd0;
                sck_r <= ~sck_r;
                ecnt  <= ecnt + 4'd1;
                if (cpha == 1'b0) begin
                    if (ecnt[0]) begin
                        rx <= {rx[6:0], miso_i};
                        if (ecnt != 4'd15) begin
                            mosi_r <= tx[7];
                            tx     <= {tx[6:0], 1'b0};
                        end
                    end
                end else begin
                    if (!ecnt[0]) begin
                        if (ecnt != 4'd0) begin
                            mosi_r <= tx[7];
                            tx     <= {tx[6:0], 1'b0};
                        end
                    end else begin
                        rx <= {rx[6:0], miso_i};
                    end
                end
                if (ecnt == 4'd15) begin
                    busy <= 1'b0;
                    if (tcnt == sper_q[7:6]) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
            end else begin
                hcnt <= hcnt + 12'd1;
            end
        end
    end
endmodule
