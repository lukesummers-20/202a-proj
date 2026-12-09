module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;
    assign dout    = mem[rp];

    always_ff @(posedge clk_i) begin
        if (do_push && !clr) begin
            mem[wp] <= din;
        end
    end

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
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop && !do_push) cnt <= cnt - 3'd1;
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

    typedef enum logic [1:0] {S_IDLE, S_BUSY, S_FIN} state_t;
    state_t st; logic sck_r;

    // configuration registers
    logic       spie;
    logic       spe;
    logic       cpha;
    logic       cpol;
    logic [1:0] spr;
    logic       rsv_c;
    logic [1:0] espr;
    logic [3:0] rsv_e;
    logic [1:0] icnt;

    // status
    logic       spif;
    logic       wcol;
    logic [1:0] xcnt;

    // engine
    logic [11:0] hcnt;
    logic [11:0] hm1;
    logic [4:0]  kcnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;

    // FIFOs
    logic [7:0] wf_dout;
    logic [7:0] rf_dout;
    logic       wfull;
    logic       wempty;
    logic       rfull;
    logic       rempty;

    logic       wf_push;
    logic       wf_pop;
    logic       rf_push;
    logic       rf_pop;
    logic       start;
    logic       acc;
    logic [7:0] rd;

    assign acc   = cyc_i && stb_i && !ack_o;
    assign start = spe && (st == S_IDLE) && !wempty;
    assign wf_pop = start;
    assign wf_push = acc && we_i && (adr_i == 2'd2) && spe && !wfull;
    assign rf_push = (st == S_FIN) && spe;
    assign rf_pop  = acc && !we_i && (adr_i == 2'd2);

    always_comb begin
        case (({espr, spr}))
            4'd0:    hm1 = 12'd0;
            4'd1:    hm1 = 12'd1;
            4'd2:    hm1 = 12'd3;
            4'd3:    hm1 = 12'd15;
            4'd4:    hm1 = 12'd31;
            4'd5:    hm1 = 12'd7;
            4'd6:    hm1 = 12'd63;
            4'd7:    hm1 = 12'd127;
            4'd8:    hm1 = 12'd255;
            4'd9:    hm1 = 12'd511;
            4'd10:   hm1 = 12'd1023;
            4'd11:   hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0:    rd = {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
            2'd1:    rd = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rd = rf_dout;
            default: rd = {icnt, rsv_e, espr};
        endcase
    end

    spi_fifo u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(!spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .full(wfull), .empty(wempty)
    );

    spi_fifo u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(!spe),
        .push(rf_push), .pop(rf_pop), .din(rx_sh),
        .dout(rf_dout), .full(rfull), .empty(rempty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spie   <= 1'b0;
            spe    <= 1'b0;
            cpha   <= 1'b0;
            cpol   <= 1'b0;
            spr    <= 2'd0;
            rsv_c  <= 1'b0;
            espr   <= 2'd0;
            rsv_e  <= 4'd0;
            icnt   <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            xcnt   <= 2'd0;
            hcnt   <= 12'd0;
            kcnt   <= 5'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            st     <= S_IDLE;
            sck_r <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif && spie;
            if (acc) dat_o <= rd;

            // bus writes
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: begin
                        spie  <= dat_i[7];
                        spe   <= dat_i[6];
                        rsv_c <= dat_i[5];
                        cpol  <= dat_i[3];
                        cpha  <= dat_i[2];
                        spr   <= dat_i[1:0];
                    end
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin
                        if (spe && wfull) wcol <= 1'b1;
                    end
                    default: begin
                        espr  <= dat_i[1:0];
                        rsv_e <= dat_i[5:2];
                        icnt  <= dat_i[7:6];
                    end
                endcase
            end

            // transfer engine and block counting
            if (!spe) begin
                st     <= S_IDLE;
                sck_r  <= 1'b0;
                hcnt   <= 12'd0;
                kcnt   <= 5'd0;
                xcnt   <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
            end else begin
                case (st)
                    S_FIN: begin
                        st <= S_IDLE;
                        if (xcnt == icnt) begin
                            spif <= 1'b1;
                            xcnt <= 2'd0;
                        end else begin
                            xcnt <= xcnt + 2'd1;
                        end
                    end
                    S_BUSY: begin
                        if (hcnt == hm1) begin
                            hcnt  <= 12'd0;
                            sck_r <= ~sck_r;
                            kcnt  <= kcnt + 5'd1;
                            if (kcnt[0] == cpha) begin
                                mosi_o <= tx_sh[7];
                                tx_sh  <= tx_sh << 1;
                            end
                            if (kcnt[0] != cpha) begin
                                rx_sh <= {rx_sh[6:0], miso_i};
                            end
                            if (kcnt == 5'd16) begin
                                st <= S_FIN;
                            end
                        end else begin
                            hcnt <= hcnt + 12'd1;
                        end
                    end
                    default: begin
                        if (!wempty) begin
                            st   <= S_BUSY;
                            hcnt <= 12'd0;
                            kcnt <= 5'd1;
                            if (cpha) begin
                                tx_sh <= wf_dout;
                            end else begin
                                tx_sh  <= wf_dout << 1;
                                mosi_o <= wf_dout[7];
                            end
                        end else begin
                            sck_r <= cpol;
                        end
                    end
                endcase
            end
        end
    end

    assign sck_o = sck_r;

endmodule
