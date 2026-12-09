module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       flush_i,
    input  logic       push_i,
    input  logic       pop_i,
    input  logic [7:0] din_i,
    output logic [7:0] dout_o,
    output logic       empty_o,
    output logic       full_o
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign do_push = push_i & ~full_o;
    assign do_pop  = pop_i  & ~empty_o;
    assign dout_o  = mem[rp];
    assign empty_o = (cnt == 3'd0);
    assign full_o  = (cnt == 3'd4);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (flush_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din_i;
                wp <= wp + 2'd1;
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
    typedef enum logic {S_IDLE, S_BUSY} state_t;

    state_t      state;
    logic [7:0]  spcr;
    logic [7:0]  sper;
    logic        spif;
    logic        wcol;
    logic        ack_q;
    logic [11:0] hcnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic [1:0]  xcnt;
    logic [11:0] half_m1;

    logic        spe;
    logic        cpol;
    logic        cpha;
    logic [1:0]  spr;
    logic [1:0]  espr;
    logic [1:0]  icnt;
    logic [3:0]  code;

    logic        acc;
    logic        start;
    logic        done;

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

    logic [7:0]  rd_mux;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spr  = spcr[1:0];
    assign espr = sper[1:0];
    assign icnt = sper[7:6];
    assign code = {espr, spr};

    assign acc   = cyc_i & stb_i & ~ack_q;
    assign start = spe & (state == S_IDLE) & ~wf_empty;
    assign done  = (state == S_BUSY) & (hcnt == half_m1) & (ecnt == 4'd15);

    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe;
    assign wf_pop  = start;
    assign rf_push = done & spe;
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2);
    assign rf_din  = {rx_sh[6:0], miso_i};

    always_comb begin
        case (code)
            4'd0:    half_m1 = 12'd0;
            4'd1:    half_m1 = 12'd1;
            4'd2:    half_m1 = 12'd3;
            4'd3:    half_m1 = 12'd15;
            4'd4:    half_m1 = 12'd31;
            4'd5:    half_m1 = 12'd7;
            4'd6:    half_m1 = 12'd63;
            4'd7:    half_m1 = 12'd127;
            4'd8:    half_m1 = 12'd255;
            4'd9:    half_m1 = 12'd511;
            4'd10:   half_m1 = 12'd1023;
            4'd11:   half_m1 = 12'd2047;
            default: half_m1 = 12'd0;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = spcr;
            2'd1:    rd_mux = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_mux = rf_dout;
            default: rd_mux = sper;
        endcase
    end

    assign mosi_o = tx_sh[7];
    assign inta_o = spif & spcr[7];

    spi_fifo4 u_wfifo (
        .clk_i   (clk_i),
        .rst_i   (rst_i),
        .flush_i (~spe),
        .push_i  (wf_push),
        .pop_i   (wf_pop),
        .din_i   (dat_i),
        .dout_o  (wf_dout),
        .empty_o (wf_empty),
        .full_o  (wf_full)
    );

    spi_fifo4 u_rfifo (
        .clk_i   (clk_i),
        .rst_i   (rst_i),
        .flush_i (~spe),
        .push_i  (rf_push),
        .pop_i   (rf_pop),
        .din_i   (rf_din),
        .dout_o  (rf_dout),
        .empty_o (rf_empty),
        .full_o  (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_q  <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            state  <= S_IDLE;
            hcnt   <= 12'd0;
            ecnt   <= 4'd0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
            xcnt   <= 2'd0;
            sck_o  <= 1'b0;
        end else begin
            ack_q <= acc;
            ack_o <= acc;

            if (acc && !we_i)
                dat_o <= rd_mux;

            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7], dat_i[6], dat_i[5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                state <= S_IDLE;
                sck_o <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                xcnt  <= 2'd0;
            end else begin
                if (acc && we_i && (adr_i == 2'd2) && wf_full)
                    wcol <= 1'b1;

                if (state == S_IDLE) begin
                    sck_o <= cpol;
                    if (start) begin
                        state <= S_BUSY;
                        hcnt  <= 12'd0;
                        ecnt  <= 4'd0;
                        tx_sh <= wf_dout;
                    end
                end else begin
                    if (hcnt == half_m1) begin
                        hcnt  <= 12'd0;
                        sck_o <= ~sck_o;
                        ecnt  <= ecnt + 4'd1;
                        if (ecnt[0]) begin
                            // trailing edge: sample miso
                            rx_sh <= {rx_sh[6:0], miso_i};
                            if (!cpha)
                                tx_sh <= {tx_sh[6:0], 1'b0};
                            if (ecnt == 4'd15) begin
                                state <= S_IDLE;
                                if (xcnt == icnt) begin
                                    xcnt <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    xcnt <= xcnt + 2'd1;
                                end
                            end
                        end else begin
                            // leading edge
                            if (cpha && (ecnt != 4'd0))
                                tx_sh <= {tx_sh[6:0], 1'b0};
                        end
                    end else begin
                        hcnt <= hcnt + 12'd1;
                    end
                end
            end
        end
    end

endmodule
